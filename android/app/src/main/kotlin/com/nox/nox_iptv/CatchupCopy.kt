// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.URI
import org.json.JSONObject

/** The provider has no such replay (asking again won't help). */
class CopyRefused(message: String = GONE) : IOException(message) {
    companion object {
        const val GONE = "This programme is not available in catch-up."

        /** Encrypted, or the sound in a stream of its own. */
        const val CANT_SAVE = "This channel's catch-up can't be saved."
    }
}

/** A cut, in our own words (a message from elsewhere may hold the link). */
class CopyProblem(message: String) : IOException(message)

/** Not a cut: waiting, stopped, no room. [CatchupCopy] lets it through. */
interface NotACut

/** One answer: its code, headers and body, read piece by piece. */
abstract class CopyAnswer {
    abstract val code: Int

    /** Where it came from, after redirects. */
    abstract val url: String
    abstract fun header(name: String): String?
    protected abstract val body: InputStream

    /** Closes the connection; any thread may. */
    abstract fun drop()

    private var ahead: ByteArray? = null
    private var ended = false
    private val buf = ByteArray(64 * 1024)

    /** Done with it: read to its end, its connection serves the next request. */
    fun close() {
        try {
            if (ended) body.close() else drop()
        } catch (_: Exception) {
        }
    }

    val type: String get() = (header("Content-Type") ?: "").lowercase()

    /** The next piece; null = the end. */
    fun read(): ByteArray? {
        ahead?.let {
            ahead = null
            if (it.isNotEmpty()) return it
        }
        while (true) {
            val n = if (ended) -1 else body.read(buf)
            if (n < 0) {
                ended = true
                return null
            }
            if (n > 0) return buf.copyOf(n)
        }
    }

    /** The first [n] bytes (fewer when there aren't), still to be read. */
    fun peek(n: Int): ByteArray {
        val out = ByteArrayOutputStream()
        while (out.size() < n) out.write(read() ?: break)
        return out.toByteArray().also { ahead = it }
    }

    /** The whole body as text (a playlist: at most 16 MB). */
    fun text(): String {
        val out = ByteArrayOutputStream()
        while (true) {
            out.write(read() ?: break)
            if (out.size() > 16 shl 20) throw CopyProblem("playlist too long")
        }
        return out.toByteArray().toString(Charsets.UTF_8)
    }
}

/**
 * Saving a past programme from a channel's catch-up into one file, without any player
 * ([CatchupSave] runs it). The Dart twin is `CatchupCopy` in lib/services/catchup_copy.dart
 * (computers): a rule changed here is changed there, and both have the same tests.
 *
 * The link is the replay's own (Dart `CatchupSavePlan`). Two shapes of answer:
 *
 * - a `.ts`: copied byte for byte. A cut is picked up where it was (`Range`), or, from a server
 *   without `Range`, by asking for a later minute and leaving out what the file already has
 *   ([TsReel]'s clock);
 * - an HLS list (also behind a `.ts` link): every segment from the first, in order. A cut asks for
 *   the list again and carries on at the segment it was in.
 *
 * It ends by itself: the answer is complete, the list has ended, or the length asked for is there.
 * One request at a time, always.
 */
class CatchupCopy(
    /** The replay's link, then the one to ask when it is refused (Xtream: `.m3u8`, then `.ts`). */
    private val links: List<String>,
    /** (seconds after the start, the link from there), in order. */
    private val later: List<Pair<Int, String>>,
    /** The length asked for. */
    private val spanSec: Int,
    val state: State,
    /** One request, redirects followed; from / to = a `Range` (to -1 = the end). */
    private val get: (url: String, from: Long, to: Long) -> CopyAnswer,
    /** After every piece received: speed limit, status, room. It throws ([NotACut]) to stop. */
    private val tick: (n: Int) -> Unit,
    private val nap: (ms: Long) -> Unit,
    /** The file's size, as soon as the server says it. */
    private val room: (total: Long) -> Unit = {},
    /** It went another way ([state] says which already): never a link in it. */
    private val log: (line: String) -> Unit = {},
) {
    companion object {
        /**
         * Past the length asked for by this much, it stops (a server that ignores the length, a
         * list that goes on like the channel).
         */
        const val OVER = 30

        /** Shorter than asked by more than this, something is missing. */
        const val SHORT_BY = 60

        private val REFUSED = setOf(400, 404, 410, 416)
        private val BUSY = setOf(401, 403, 458, 509)

        private fun check(code: Int) {
            if (code == 200 || code == 206) return
            if (code in REFUSED) throw CopyRefused()
            // Often "too many connections": asked again, like a download.
            if (code in BUSY) throw CopyProblem("The provider refused the download (HTTP $code)")
            throw CopyProblem("HTTP $code")
        }

        private fun isTs(head: ByteArray) =
            head.isNotEmpty() && head[0] == 0x47.toByte() && (head.size <= 188 || head[188] == 0x47.toByte())

        private fun isList(head: ByteArray) =
            head.toString(Charsets.UTF_8).trimStart('\uFEFF', ' ', '\r', '\n', '\t').startsWith("#EXTM3U")

        /** An error page or message where the video should be (or nothing at all). */
        private fun isPage(head: ByteArray, type: String): Boolean {
            if (isTs(head)) return false
            if (head.isEmpty() || type.startsWith("text/") || type.contains("json")) return true
            val text = head.toString(Charsets.UTF_8).trimStart()
            return text.startsWith("<") || text.startsWith("{")
        }
    }

    /** How far a save got, kept in its `.status` file so a cut, a pause or a restart carries on. */
    class State {
        /** Which of the links answers. */
        var link = 0

        /** "" (nothing answered yet), "ts" or "hls". */
        var mode = ""

        /** Seconds of the programme in the file. */
        var sec = 0.0

        /**
         * HLS: the last segment written whole, the file's length after it, and the seconds of
         * segments the server doesn't have.
         */
        var seq = -1L
        var at = 0L
        var gap = 0.0

        /**
         * `.ts`: the later link in use (-1 = the first one), where its answer starts in the file,
         * how much of the answer was left out, its length, no `Range` from this server, the
         * seconds saved when it was asked and how many requests in a row brought nothing.
         */
        var later = -1
        var base = 0L
        var cut = 0L
        var len = -1L
        var noRange = false
        var jumpSec = 0.0
        var empty = 0

        /** `.ts`: the stream's clock at the end of the file. */
        var pcr = -1L

        fun restart(link: Int) = read(JSONObject().put("link", link))

        fun toJson(): JSONObject = JSONObject()
            .put("link", link).put("mode", mode).put("sec", sec).put("seq", seq).put("at", at)
            .put("gap", gap).put("later", later).put("base", base).put("cut", cut).put("len", len)
            .put("noRange", noRange).put("jumpSec", jumpSec).put("empty", empty).put("pcr", pcr)

        fun read(o: JSONObject) {
            link = o.optInt("link", 0)
            mode = o.optString("mode", "")
            sec = o.optDouble("sec", 0.0)
            seq = o.optLong("seq", -1L)
            at = o.optLong("at", 0L)
            gap = o.optDouble("gap", 0.0)
            later = o.optInt("later", -1)
            base = o.optLong("base", 0L)
            cut = o.optLong("cut", 0L)
            len = o.optLong("len", -1L)
            noRange = o.optBoolean("noRange", false)
            jumpSec = o.optDouble("jumpSec", 0.0)
            empty = o.optInt("empty", 0)
            pcr = o.optLong("pcr", -1L)
        }
    }

    /** The file's length. */
    var bytes = 0L
        private set

    private val reel by lazy { TsReel(state.pcr, state.sec) }
    private val misses = HashMap<Long, Int>()
    private var tries = 0

    /** The file's size at the end: the server's, else worked out from what came; 0 = not known yet. */
    val total: Long
        get() = when {
            state.mode == "ts" && state.len > 0 && state.later < 0 -> state.len
            state.sec < 20 || spanSec <= 0 -> 0L
            state.sec >= spanSec -> bytes
            else -> Math.round(bytes * (spanSec / state.sec))
        }

    /** Seconds of what was asked for that aren't in the file (0 = all there, or nobody can tell). */
    val missingSec: Int
        get() {
            if (state.sec <= 0) return 0
            val missing = spanSec - state.sec
            return if (missing > SHORT_BY) Math.round(missing).toInt() else 0
        }

    /**
     * Saves what's left after the [length] bytes the file has. Returns when there is nothing more
     * to get; throws [CopyRefused] when the provider has none of it, anything else = ask again
     * later.
     */
    fun go(length: Long, write: (ByteArray) -> Unit) {
        bytes = length
        val out = { data: ByteArray ->
            write(data)
            bytes += data.size
        }
        while (true) {
            try {
                if (ask(out)) return
            } catch (e: CopyRefused) {
                // What came stays: the archive has moved past the rest.
                if (bytes > 0) return
                if (!nextLink("refused")) throw e
            } catch (e: IOException) {
                if (e !is NotACut) noteFailure()
                throw e
            }
        }
    }

    /** Three failures in a row before the first byte: the other link. */
    private fun noteFailure() {
        if (bytes > 0) {
            tries = 0
        } else if (++tries >= 3 && nextLink("no answer")) {
            tries = 0
        }
    }

    private fun nextLink(why: String): Boolean {
        if (state.link + 1 >= links.size) return false
        state.restart(state.link + 1)
        log("link ${state.link} $why, asking the other one")
        return true
    }

    /** One request; true = finished. */
    private fun ask(write: (ByteArray) -> Unit): Boolean {
        val ts = state.mode == "ts"
        val onLater = state.later >= 0 && state.later < later.size
        val url = if (onLater) later[state.later].second else links[state.link]
        // Nothing of this answer in the file yet: from its first byte.
        if (ts && bytes == state.base) {
            state.cut = 0L
            state.len = -1L
        }
        val offset = if (ts) bytes - state.base + state.cut else 0L
        if (ts && state.len > 0 && offset >= state.len) return more()
        if (offset > 0 && state.noRange) return !jump()
        val a = get(url, offset, -1L)
        try {
            val code = a.code
            if (code == 416 && offset > 0) {
                state.len = offset
                return more()
            }
            check(code)
            if (offset > 0 && code == 200) {
                // The server sends the whole thing again.
                state.noRange = true
                return !jump()
            }
            if (offset == 0L) {
                val head = a.peek(376)
                if (isList(head)) {
                    state.mode = "hls"
                    return hls(a.url, a.text(), write)
                }
                if (state.mode == "hls") throw CopyProblem("no playlist in the answer")
                if (isPage(head, a.type)) throw CopyRefused()
                state.mode = "ts"
            }
            if (state.len <= 0) {
                val length = a.header("Content-Length")?.toLongOrNull() ?: -1L
                state.len = Regex("/(\\d+)$").find(a.header("Content-Range") ?: "")
                    ?.groupValues?.get(1)?.toLongOrNull()
                    ?: if (length > 0) offset + length else -1L
                if (bytes == 0L && state.len > 0) room(state.len)
            }
            if (onLater && bytes == state.base) reel.join(later[state.later].first)
            while (true) {
                val data = a.read()
                val keep = if (data == null) reel.rest() else reel.keep(data)
                state.cut += reel.takeDropped()
                if (keep.isNotEmpty()) write(keep)
                state.sec = reel.seconds
                state.pcr = reel.lastPcr
                if (data == null) break
                tick(data.size)
                if (state.sec >= spanSec + OVER) return true
            }
            if (state.len > 0 && bytes - state.base + state.cut < state.len) {
                throw CopyProblem("connection closed early")
            }
            return more()
        } finally {
            a.close()
        }
    }

    /**
     * The answer ended. Shorter than asked: the rest from where it stopped, until three requests in
     * a row bring nothing new.
     */
    private fun more(): Boolean {
        if (state.sec <= 0 || state.sec >= spanSec - SHORT_BY) return true
        if (state.later >= 0 && state.sec - state.jumpSec < 10) {
            if (++state.empty >= 3) return true
            nap(5000L)
        } else {
            state.empty = 0
        }
        return !jump()
    }

    /**
     * The next request starts at a later minute; false = there is none (or nobody knows how far the
     * file got).
     */
    private fun jump(): Boolean {
        val i = later.indexOfLast { it.first > 0 && it.first <= state.sec }
        if (i < 0) return false
        state.later = i
        state.base = bytes
        state.cut = 0L
        state.len = -1L
        state.noRange = false
        state.jumpSec = state.sec
        log("carrying on from +${later[i].first} s (${Math.round(state.sec)} s saved)")
        return true
    }

    private fun text(url: String): Pair<String, String> {
        val a = get(url, 0L, -1L)
        try {
            check(a.code)
            return Pair(a.url, a.text())
        } finally {
            a.close()
        }
    }

    private fun hls(from: String, first: String, write: (ByteArray) -> Unit): Boolean {
        var at = from
        var list = HlsList.parse(first)
        var link = at
        fun load() {
            val (url, text) = text(link)
            at = url
            list = HlsList.parse(text)
        }
        if (list.variants.isNotEmpty()) {
            link = resolve(at, list.best ?: throw CopyRefused(CopyRefused.CANT_SAVE))
            load()
        }
        var waited = 0L
        while (true) {
            if (list.locked) throw CopyRefused(CopyRefused.CANT_SAVE)
            var fresh = false
            for (s in list.segments) {
                if (s.seq <= state.seq) continue
                if (state.sec >= spanSec + OVER) return true
                segment(at, s, write)
                fresh = true
            }
            if (list.ended || state.sec >= spanSec) return true
            // A list that grows as it goes.
            if (fresh) waited = 0L
            if (waited >= maxOf(60, list.target * 4) * 1000L) return true
            val wait = list.target * 500L
            nap(wait)
            waited += wait
            load()
        }
    }

    private fun resolve(base: String, link: String): String = try {
        URI(base).resolve(link).toString()
    } catch (_: Exception) {
        java.net.URL(java.net.URL(base), link).toString()
    }

    private fun segment(list: String, s: HlsPart, write: (ByteArray) -> Unit) {
        // In the file already, from before a cut in this segment.
        var have = maxOf(0L, bytes - state.at)
        var size = 0L
        val map = s.map
        val parts = if (map != null && (state.at == 0L || s.newMap)) listOf(map, s.file) else listOf(s.file)
        for (p in parts) {
            val a = get(resolve(list, p.uri), p.from, if (p.length < 0) -1L else p.from + p.length - 1)
            try {
                if (a.code == 404 || a.code == 410) {
                    val n = (misses[s.seq] ?: 0) + 1
                    misses[s.seq] = n
                    if (n < 3) throw CopyProblem("segment HTTP ${a.code}")
                    // The first ones aren't there: neither is the programme.
                    if (bytes == 0L && misses.size >= 3) throw CopyRefused()
                    state.seq = s.seq
                    state.gap += s.seconds
                    state.at = bytes
                    log("a segment is missing (${Math.round(s.seconds)} s)")
                    return
                }
                if (a.code != 200 && a.code != 206) {
                    throw CopyProblem(
                        if (a.code in BUSY) "The provider refused the download (HTTP ${a.code})"
                        else "segment HTTP ${a.code}"
                    )
                }
                // The whole file where a part of it was asked for.
                var ahead = if (p.from > 0 && a.code == 200) p.from else 0L
                var left = if (p.length < 0) -1L else p.length
                val length = a.header("Content-Length")?.toLongOrNull() ?: -1L
                var got = 0L
                while (left != 0L) {
                    val data = a.read() ?: break
                    got += data.size
                    var start = minOf(ahead, data.size.toLong()).toInt()
                    ahead -= start
                    var end = data.size
                    if (left >= 0) {
                        end = minOf(end.toLong(), start + left).toInt()
                        left -= end - start
                    }
                    size += end - start
                    val k = minOf(have, (end - start).toLong()).toInt()
                    have -= k
                    start += k
                    if (end > start) {
                        write(if (start == 0 && end == data.size) data else data.copyOfRange(start, end))
                    }
                    tick(data.size)
                }
                if (left > 0 || (left < 0 && length > 0 && got < length)) {
                    throw CopyProblem("connection closed early")
                }
            } finally {
                a.close()
            }
        }
        state.seq = s.seq
        state.at += size
        state.sec += s.seconds
    }
}
