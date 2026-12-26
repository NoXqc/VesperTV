// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import java.io.File
import java.io.IOException
import java.nio.file.Files
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** V-Musik's songs kept on the phone: one file, and the list that says where each piece starts. */
class MusicDownloadsTest {
    private lateinit var folder: File
    private val asked = mutableListOf<String>()
    private val web = mutableMapOf<String, ByteArray>()

    /** Addresses that fail this many times first, and how. */
    private val trouble = mutableMapOf<String, Pair<Int, () -> Exception>>()

    private val list = "https://a.example/list.m3u8"

    @Before
    fun setUp() {
        folder = Files.createTempDirectory("vmusik").toFile()
        web[list] = (
            "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-TARGETDURATION:7\n" +
                "#EXTINF:5.24,\nhttps://b.example/x|1,2/one\n#EXTINF:6.96,\ntwo\n#EXTINF:1.5,\nthree\n#EXT-X-ENDLIST\n"
            ).toByteArray()
        web["https://b.example/x|1,2/one"] = ByteArray(70_000) { 1 }
        web["https://a.example/two"] = ByteArray(50) { 2 }
        web["https://a.example/three"] = ByteArray(7) { 3 }
    }

    @After
    fun tearDown() {
        folder.deleteRecursively()
    }

    private fun saver(cutAt: Pair<String, Int>? = null) = MusicSongSaver(folder) { address ->
        asked += address
        trouble[address]?.let { (left, error) ->
            if (left > 0) {
                trouble[address] = left - 1 to error
                throw error()
            }
        }
        val whole = web[address] ?: throw MusicPieceRefused(404)
        val sent = if (cutAt?.first == address) whole.copyOf(cutAt.second) else whole
        val input = sent.inputStream()
        object : MusicPiece {
            override val length = whole.size.toLong()
            override fun read(buffer: ByteArray) = input.read(buffer)
            override fun close() = Unit
        }
    }

    @Test
    fun aSongIsOneFileAndAListOfItsPieces() {
        val saved = saver().save(list, "ab12", waitMs = 0)
        assertEquals(70_057L, saved.bytes)
        assertEquals(13.7, saved.seconds, 0.001)
        assertEquals(3, saved.pieces)
        val whole = web["https://b.example/x|1,2/one"]!! + web["https://a.example/two"]!! + web["https://a.example/three"]!!
        assertArrayEquals(whole, File(folder, "ab12.aac").readBytes())

        // The player reads it as any list: the pieces lie one behind the other.
        val back = HlsList.parse(File(folder, "ab12.m3u8").readText())
        assertTrue(back.ended)
        assertEquals(7, back.target)
        assertEquals(
            listOf(HlsFile("ab12.aac", 0, 70_000), HlsFile("ab12.aac", 70_000, 50), HlsFile("ab12.aac", 70_050, 7)),
            back.segments.map { it.file },
        )
        assertEquals(listOf(5.24, 6.96, 1.5), back.segments.map { it.seconds })
        assertEquals(setOf("ab12.aac", "ab12.m3u8"), folder.list()!!.toSet())
    }

    @Test
    fun aPieceThatFailsIsReadAgainFromItsStart() {
        trouble["https://a.example/two"] = 2 to { IOException("reset") }
        saver().save(list, "ab12", waitMs = 0)
        assertEquals(3, asked.count { it.endsWith("/two") })
        assertEquals(70_057L, File(folder, "ab12.aac").length())
    }

    @Test
    fun aPieceCutShortIsNotASong() {
        assertThrows(IOException::class.java) {
            saver(cutAt = "https://b.example/x|1,2/one" to 40_000).save(list, "ab12", waitMs = 0)
        }
        assertEquals(3, asked.count { it.endsWith("/one") })
        assertEquals(0, folder.list()!!.size)
    }

    @Test
    fun aRefusalIsNotAskedAgain() {
        web.remove("https://a.example/two")
        val e = assertThrows(MusicPieceRefused::class.java) { saver().save(list, "ab12", waitMs = 0) }
        assertEquals("http", MusicSongSaver.codeOf(e, Long.MAX_VALUE))
        assertEquals(1, asked.count { it.endsWith("/two") })
        assertEquals(0, folder.list()!!.size)
    }

    @Test
    fun anythingButAPlainWholeListIsRefused() {
        fun refuses(text: String) {
            web[list] = text.toByteArray()
            assertThrows(MusicSongUnsupported::class.java) { saver().save(list, "ab12", waitMs = 0) }
        }
        refuses("#EXTM3U\n#EXTINF:5,\ntwo\n")
        refuses("#EXTM3U\n#EXT-X-ENDLIST\n")
        refuses("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n#EXTINF:5,\ntwo\n#EXT-X-ENDLIST\n")
        refuses("#EXTM3U\n#EXT-X-MAP:URI=\"init\"\n#EXTINF:5,\ntwo\n#EXT-X-ENDLIST\n")
        refuses("#EXTM3U\n#EXTINF:5,\n#EXT-X-BYTERANGE:10@0\ntwo\n#EXT-X-ENDLIST\n")
    }

    @Test
    fun aCancelledSongLeavesNothing() {
        lateinit var one: MusicSongSaver
        one = MusicSongSaver(folder) { address ->
            val input = web[address]!!.inputStream()
            object : MusicPiece {
                override val length = -1L
                override fun read(buffer: ByteArray): Int {
                    if (address.endsWith("/two")) one.cancelled = true
                    return input.read(buffer)
                }
                override fun close() = Unit
            }
        }
        val e = assertThrows(IOException::class.java) { one.save(list, "ab12", waitMs = 0) }
        assertEquals("cancelled", MusicSongSaver.codeOf(e, Long.MAX_VALUE))
        assertEquals(0, folder.list()!!.size)
    }

    @Test
    fun aFullPhoneIsSaidAsSuch() {
        assertEquals("space", MusicSongSaver.codeOf(IOException("ENOSPC"), 1_000_000))
        assertEquals("network", MusicSongSaver.codeOf(IOException("reset"), Long.MAX_VALUE))
        assertEquals("unsupported", MusicSongSaver.codeOf(MusicSongUnsupported("x"), Long.MAX_VALUE))
    }

    @Test
    fun namesMatchDarts() {
        // The same address and answer are in test/music_downloads_test.dart.
        val small = "https://lh3.googleusercontent.com/abc-DEF=w226-h226-l90-rj"
        val large = "https://lh3.googleusercontent.com/abc-DEF=w544-h544-l90-rj"
        assertEquals("e6046fceddbbc27bc1a522df38d342c4.jpg", MusicSongFiles.coverName(small))
        assertEquals(MusicSongFiles.coverName(small), MusicSongFiles.coverName(large))
        assertTrue(MusicSongFiles.isName("64517734"))
        assertFalse(MusicSongFiles.isName("../x"))
        assertFalse(MusicSongFiles.isName(""))
    }
}
