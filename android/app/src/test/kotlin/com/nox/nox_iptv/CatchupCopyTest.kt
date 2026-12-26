// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** The same cases as test/catchup_copy_test.dart: Android's copy of a replay and the computers' agree. */
class CatchupCopyTest {
    /**
     * A TS recording: 10 clock packets a second, 3 packets each tenth, every packet different, so a
     * repeat or a hole in a file shows.
     */
    private fun ts(from: Int, to: Int, clockAt: Long = 0L): ByteArray {
        val out = ByteArrayOutputStream()
        for (t in from * 10 until to * 10) {
            for (k in 0 until 3) {
                val p = ByteArray(188) { 0xFF.toByte() }
                p[0] = 0x47
                p[1] = 0x01
                p[2] = 0x00
                if (k == 0) {
                    p[3] = 0x30
                    p[4] = 7
                    p[5] = 0x10
                    val base = (clockAt * 90000 + t * 9000L) % (1L shl 33)
                    p[6] = (base shr 25).toByte()
                    p[7] = (base shr 17).toByte()
                    p[8] = (base shr 9).toByte()
                    p[9] = (base shr 1).toByte()
                    p[10] = (((base and 1) shl 7) or 0x7E).toByte()
                    p[11] = 0
                } else {
                    p[3] = 0x10
                }
                ByteBuffer.wrap(p).putInt(20, t * 3 + k)
                out.write(p)
            }
        }
        return out.toByteArray()
    }

    /** What the provider does with one request; [cutAt] = the connection drops after this many bytes. */
    private class Reply(
        val code: Int,
        val bytes: ByteArray,
        val headers: MutableMap<String, String>,
        val cutAt: Int? = null,
    )

    private fun reply(
        body: ByteArray,
        code: Int = 200,
        type: String = "video/mp2t",
        length: Boolean = true,
        cutAt: Int? = null,
    ) = Reply(
        code, body,
        mutableMapOf("Content-Type" to type).also { if (length) it["Content-Length"] = "${body.size}" },
        cutAt,
    )

    private fun list(text: String) = reply(text.toByteArray(), type = "application/vnd.apple.mpegurl")

    private inner class Provider {
        val links = HashMap<String, (from: Long, to: Long) -> Reply>()
        val asked = mutableListOf<String>()
        var open = 0
        var mostOpen = 0

        /** A file that answers `Range` (or doesn't: [ranges] false). */
        fun file(
            url: String, body: ByteArray, ranges: Boolean = true, length: Boolean = true,
            cuts: List<Int> = emptyList(),
        ) {
            val left = cuts.toMutableList()
            links[url] = { from, to ->
                val part = ranges && (from > 0 || to >= 0)
                if (part && from >= body.size) {
                    reply(ByteArray(0), code = 416)
                } else {
                    val bytes = if (part) {
                        body.copyOfRange(from.toInt(), if (to < 0) body.size else to.toInt() + 1)
                    } else body
                    reply(
                        bytes, code = if (part) 206 else 200, length = length,
                        cutAt = if (left.isEmpty()) null else left.removeAt(0),
                    ).also {
                        if (part) it.headers["Content-Range"] = "bytes $from-${from + bytes.size - 1}/${body.size}"
                    }
                }
            }
        }

        fun get(url: String, from: Long, to: Long): CopyAnswer {
            asked.add(url + if (from > 0 || to >= 0) " @$from" else "")
            val r = links[url]?.invoke(from, to) ?: reply(ByteArray(0), code = 404)
            open++
            mostOpen = maxOf(mostOpen, open)
            return object : CopyAnswer() {
                private var gone = false
                private fun leave() {
                    if (!gone) open--
                    gone = true
                }

                override val code = r.code
                override val url = url
                override fun header(name: String) = r.headers[name]
                override val body = object : InputStream() {
                    var at = 0
                    override fun read(): Int = throw UnsupportedOperationException()
                    override fun read(b: ByteArray, off: Int, len: Int): Int {
                        val end = r.cutAt ?: r.bytes.size
                        if (at >= end) {
                            if (r.cutAt != null) throw IOException("Connection reset")
                            // Read to its end: the server is done with it.
                            leave()
                            return -1
                        }
                        val n = minOf(len, end - at, 1000)
                        System.arraycopy(r.bytes, at, b, off, n)
                        at += n
                        return n
                    }

                    override fun close() = leave()
                }

                override fun drop() = leave()
            }
        }
    }

    private class Saved(val file: ByteArray, val state: CatchupCopy.State, val copy: CatchupCopy, val drops: Int)

    /**
     * Runs [links] to the end like the recorder does: again after a drop, on what the file has.
     * [fresh] = after a drop only the saved state is left (the app was closed).
     */
    private fun save(
        at: Provider, links: List<String>, span: Int, later: List<Pair<Int, String>> = emptyList(),
        fresh: Boolean = false,
    ): Saved {
        val file = ByteArrayOutputStream()
        var state = CatchupCopy.State()
        fun make() = CatchupCopy(links, later, span, state, at::get, {}, {})
        var copy = make()
        var drops = 0
        while (true) {
            try {
                copy.go(file.size().toLong()) { file.write(it) }
                return Saved(file.toByteArray(), state, copy, drops)
            } catch (e: CopyRefused) {
                throw e
            } catch (e: IOException) {
                if (++drops > 30) throw e
                if (fresh) {
                    val json = state.toJson().toString()
                    state = CatchupCopy.State().also { it.read(JSONObject(json)) }
                    copy = make()
                }
            }
        }
    }

    private fun refused(message: String, run: () -> Unit) {
        try {
            run()
        } catch (e: CopyRefused) {
            assertEquals(message, e.message)
            return
        }
        fail("not refused")
    }

    private val base = "http://p/timeshift/u/p/60/2026-12-23:20-00"
    private val hls = "$base/7.m3u8"
    private val ts = "$base/7.ts"
    private val p = Provider()

    private fun media(n: Int, ended: Boolean = true, head: String = "") =
        "#EXTM3U\n#EXT-X-TARGETDURATION:10\n#EXT-X-MEDIA-SEQUENCE:0\n$head" +
            (0 until n).joinToString("") { "#EXTINF:10.0,\nseg$it.ts\n" } +
            (if (ended) "#EXT-X-ENDLIST\n" else "")

    private fun segments(n: Int) {
        for (i in 0 until n) p.file("$base/seg$i.ts", ts(i * 10, i * 10 + 10))
    }

    @Test
    fun hls_everySegmentFromTheFirst_oneRequestAtATime() {
        p.links[hls] = { _, _ -> list(media(12)) }
        segments(12)
        val r = save(p, listOf(hls, ts), 120)
        assertArrayEquals(ts(0, 120), r.file)
        assertEquals(0, r.copy.missingSec)
        assertEquals(1, p.mostOpen)
        assertEquals(0, p.open)
        assertEquals(13, p.asked.size)
    }

    @Test
    fun hls_masterList_theBestPicture() {
        p.links[hls] = { _, _ ->
            list(
                "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000\nlow.m3u8\n" +
                    "#EXT-X-STREAM-INF:BANDWIDTH=5000000,CODECS=\"avc1,mp4a\"\nsub/high.m3u8\n"
            )
        }
        p.links["$base/sub/high.m3u8"] = { _, _ -> list(media(2)) }
        p.file("$base/sub/seg0.ts", ts(0, 10))
        p.file("$base/sub/seg1.ts", ts(10, 20))
        assertArrayEquals(ts(0, 20), save(p, listOf(hls), 20).file)
    }

    @Test
    fun hls_cutInTheMiddleOfASegment_carriesOn() {
        for (fresh in listOf(false, true)) {
            p.links[hls] = { _, _ -> list(media(6)) }
            segments(6)
            p.file("$base/seg3.ts", ts(30, 40), cuts = listOf(5000, 30000))
            val r = save(p, listOf(hls), 60, fresh = fresh)
            assertEquals(2, r.drops)
            assertArrayEquals(ts(0, 60), r.file)
            assertEquals(0, r.copy.missingSec)
        }
    }

    @Test
    fun hls_segmentsTheServerLost_theRestIsSavedAndItSaysSo() {
        p.links[hls] = { _, _ -> list(media(20)) }
        segments(20)
        for (i in 4 until 14) p.links.remove("$base/seg$i.ts")
        val r = save(p, listOf(hls), 200)
        assertArrayEquals(ts(0, 40) + ts(140, 200), r.file)
        assertEquals(100, r.copy.missingSec)
        assertEquals(100.0, r.state.gap, 0.0)
    }

    @Test
    fun hls_aListThatGoesOn_endsAtTheLengthAskedFor() {
        var n = 3
        p.links[hls] = { _, _ -> list(media(n++, ended = false)) }
        segments(30)
        val r = save(p, listOf(hls), 60)
        assertTrue(r.file.size >= ts(0, 60).size)
        assertTrue(r.file.size <= ts(0, 90).size)
    }

    @Test
    fun hls_aListThatStopsGrowing_endsAndSaysWhatIsMissing() {
        p.links[hls] = { _, _ -> list(media(6, ended = false)) }
        segments(6)
        val r = save(p, listOf(hls), 600)
        assertArrayEquals(ts(0, 60), r.file)
        assertEquals(540, r.copy.missingSec)
    }

    @Test
    fun hls_fragmentedMp4_theHeaderOnce_partsOfOneFile() {
        val all = ByteArray(9000) { (it % 251).toByte() }
        p.links[hls] = { _, _ ->
            list(
                "#EXTM3U\n#EXT-X-TARGETDURATION:10\n#EXT-X-MAP:URI=\"all.mp4\",BYTERANGE=\"1000@0\"\n" +
                    "#EXTINF:10,\n#EXT-X-BYTERANGE:3000@1000\nall.mp4\n" +
                    "#EXTINF:10,\n#EXT-X-BYTERANGE:5000\nall.mp4\n#EXT-X-ENDLIST\n"
            )
        }
        for (ranges in listOf(true, false)) {
            p.file("$base/all.mp4", all, ranges = ranges)
            assertArrayEquals(all, save(p, listOf(hls), 20).file)
        }
    }

    @Test
    fun hls_encryptedOrSoundApart_theOtherLinkElseAPlainNo() {
        p.links[hls] = { _, _ -> list(media(3, head = "#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n")) }
        p.file(ts, ts(0, 30))
        assertArrayEquals(ts(0, 30), save(p, listOf(hls, ts), 30).file)
        refused(CopyRefused.CANT_SAVE) { save(p, listOf(hls), 30) }
        p.links[hls] = { _, _ ->
            list(
                "#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"a\",NAME=\"en\",URI=\"en.m3u8\"\n" +
                    "#EXT-X-STREAM-INF:BANDWIDTH=5000000,AUDIO=\"a\"\nv.m3u8\n"
            )
        }
        refused(CopyRefused.CANT_SAVE) { save(p, listOf(hls), 30) }
    }

    @Test
    fun ts_byteForByte_itsSizeKnownFromTheStart() {
        p.file(ts, ts(0, 90))
        val sizes = mutableListOf<Long>()
        val state = CatchupCopy.State()
        val copy = CatchupCopy(listOf(ts), emptyList(), 90, state, p::get, {}, {}, { sizes.add(it) })
        val out = ByteArrayOutputStream()
        copy.go(0) { out.write(it) }
        assertArrayEquals(ts(0, 90), out.toByteArray())
        assertEquals(listOf(ts(0, 90).size.toLong()), sizes)
        assertEquals(ts(0, 90).size.toLong(), copy.total)
        assertEquals(89.9, state.sec, 0.2)
    }

    @Test
    fun hlsRefused_errorPage_noAnswer_theTsLink() {
        p.file(ts, ts(0, 90))
        assertArrayEquals(ts(0, 90), save(p, listOf(hls, ts), 90).file)
        p.links[hls] = { _, _ -> reply("<html>no</html>".toByteArray(), type = "text/html") }
        assertArrayEquals(ts(0, 90), save(p, listOf(hls, ts), 90).file)
        p.links[hls] = { _, _ -> reply(ByteArray(0), code = 502) }
        val r = save(p, listOf(hls, ts), 90)
        assertArrayEquals(ts(0, 90), r.file)
        assertEquals(3, r.drops)
    }

    @Test
    fun ts_aListBehindTheLink() {
        p.links[ts] = { _, _ -> list(media(3)) }
        segments(3)
        assertArrayEquals(ts(0, 30), save(p, listOf(ts), 30).file)
    }

    @Test
    fun ts_aCutCarriesOnWithRange_midPacketToo() {
        for (fresh in listOf(false, true)) {
            p.asked.clear()
            p.file(ts, ts(0, 90), cuts = listOf(100001, 7, 50000))
            val r = save(p, listOf(ts), 90, fresh = fresh)
            assertEquals(3, r.drops)
            assertArrayEquals(ts(0, 90), r.file)
            assertEquals("$ts @100001", p.asked[1])
        }
    }

    @Test
    fun ts_noRange_asksFromALaterMinute_nothingTwiceNothingLost() {
        for (fresh in listOf(false, true)) {
            p.asked.clear()
            p.file(ts, ts(0, 300), ranges = false, cuts = listOf(188 * 3 * 1000))
            p.file("$ts?60", ts(60, 300), ranges = false)
            p.file("$ts?120", ts(120, 300), ranges = false)
            val r = save(p, listOf(ts), 300, listOf(60 to "$ts?60", 120 to "$ts?120"), fresh)
            assertEquals(listOf(ts, "$ts @564000", "$ts?60"), p.asked)
            assertArrayEquals(ts(0, 300), r.file)
            assertEquals(0, r.copy.missingSec)
        }
    }

    @Test
    fun ts_anAnswerWithoutALengthThatStopsEarly_theClockWrapsInTheJoin() {
        for (at in listOf(0L, 95443L - 125)) {
            p.file(ts, ts(0, 130, at), length = false)
            p.file("$ts?120", ts(120, 300, at), length = false)
            val r = save(p, listOf(ts), 300, listOf(120 to "$ts?120"))
            assertArrayEquals(ts(0, 300, at), r.file)
            assertEquals(299.9, r.state.sec, 0.3)
        }
    }

    @Test
    fun ts_anotherClockAfterTheJoin_allOfItStays() {
        p.file(ts, ts(0, 130), length = false)
        p.file("$ts?120", ts(120, 300, 50000), length = false)
        val r = save(p, listOf(ts), 300, listOf(120 to "$ts?120"))
        assertArrayEquals(ts(0, 130) + ts(120, 300, 50000), r.file)
    }

    @Test
    fun ts_theArchiveEndsEarly_whatCameStays() {
        p.file(ts, ts(0, 130))
        val r = save(p, listOf(ts), 300, listOf(60 to "$ts?60", 120 to "$ts?120"))
        assertArrayEquals(ts(0, 130), r.file)
        assertEquals(170.0, r.copy.missingSec.toDouble(), 1.0)
        p.file("$ts?120", ts(120, 130))
        assertArrayEquals(ts(0, 130), save(p, listOf(ts), 300, listOf(120 to "$ts?120")).file)
    }

    @Test
    fun ts_aServerThatIgnoresTheLength_isStoppedThere() {
        p.file(ts, ts(0, 900), length = false)
        val r = save(p, listOf(ts), 60)
        assertTrue(r.file.size < ts(0, 95).size)
        assertTrue(r.file.size > ts(0, 88).size)
        assertEquals(0, p.open)
    }

    @Test
    fun refusedEverywhere_saysSo() {
        refused(CopyRefused.GONE) { save(p, listOf(hls, ts), 60) }
        assertEquals(listOf(hls, ts), p.asked)
    }

    @Test
    fun tooManyConnections_askedAgain() {
        var n = 0
        p.file(ts, ts(0, 60))
        val ok = p.links[ts]!!
        p.links[ts] = { from, to -> if (++n < 3) reply(ByteArray(0), code = 458) else ok(from, to) }
        val r = save(p, listOf(ts), 60)
        assertEquals(2, r.drops)
        assertArrayEquals(ts(0, 60), r.file)
    }

    @Test
    fun waitingOrStopped_isNotAFailureOfTheLink() {
        class Wait : IOException(), NotACut
        val state = CatchupCopy.State()
        val copy = CatchupCopy(listOf(hls, ts), emptyList(), 60, state, { _, _, _ -> throw Wait() }, {}, {})
        repeat(5) {
            try {
                copy.go(0) {}
                fail()
            } catch (_: Wait) {
            }
        }
        assertEquals(0, state.link)
    }
}
