// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

import android.content.Context
import android.os.Build
import android.util.Log
import io.flutter.plugins.videoplayer.StreamRoute
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import org.json.JSONObject

/**
 * One past programme saved from a channel's catch-up (Dart `CatchupSavePlan`; computers: `_CatchupJob`
 * in lib/services/desktop_recorder.dart). [CatchupCopy] does the copying; waiting, giving way,
 * resuming and the speed limit are a download's ([Download]), in a line of their own
 * ([RecorderService.turnOf]). What came is kept when the rest can't be had.
 *
 * It asks as the replay does: the same agent and headers, the playlist's DNS, its WireGuard tunnel.
 * With a tunnel that isn't up it waits, never direct.
 */
class CatchupSave(
    context: Context,
    item: JSONObject,
    onChange: (Download) -> Unit,
    onDone: (Download) -> Unit,
) : Download(context, item, onChange, onDone) {
    override val saving get() = true

    private val alt = item.optString("alt", "")
    private val later = item.optJSONArray("later")?.let { all ->
        (0 until all.length()).mapNotNull { i ->
            all.optJSONArray(i)?.takeIf { it.length() == 2 }?.let { Pair(it.getInt(0), it.getString(1)) }
        }
    } ?: emptyList()

    /** The playlist's DNS choice ("" = the box's own) and WireGuard tunnel ("" = none). */
    @Volatile private var dns = item.optString("dns", "")
    @Volatile private var tunnel = item.optString("tunnel", "")
    @Volatile private var answer: CopyAnswer? = null

    private val progress = CatchupCopy.State()
    private lateinit var target: RecTarget
    private val copy by lazy {
        CatchupCopy(
            links = listOf(url, alt).filter { it.isNotEmpty() },
            later = later,
            spanSec = durationSec.toInt(),
            state = progress,
            get = ::request,
            tick = ::tick,
            nap = { Thread.sleep(it) },
            room = { size ->
                total = size
                if (maxBytes in 1 until size) throw Fatal("Bigger than the space left for recordings")
                val free = target.freeBytes()
                if (free != Long.MAX_VALUE && free - size < minFreeBytes) throw Fatal("Not enough storage space")
            },
            log = {
                Log.i(RecorderService.TAG, "$id: $it")
                // Another link, another place: the status says so before more is written.
                writeStatus()
            },
        )
    }

    /** The app sent the item again: the viewer's DNS, tunnel or agent may be another by now. */
    fun update(item: JSONObject) {
        dns = item.optString("dns", "")
        tunnel = item.optString("tunnel", "")
        headers = headersOf(item)
    }

    override fun ownWait(): String? =
        if (tunnel.isNotEmpty() && WireGuardEngine.current(tunnel) == null) "tunnel" else null

    override fun keepsWhatCame() = bytes > 0

    override fun abort() {
        try { answer?.drop() } catch (_: Exception) {}
    }

    override fun describe(e: Throwable): String = when (e) {
        is CopyProblem -> e.message!!
        // Its message may hold the link, and the link a login.
        is IOException -> e.javaClass.simpleName
        else -> super.describe(e)
    }

    override fun readExtra(o: JSONObject) {
        o.optJSONObject("copy")?.let {
            progress.read(it)
            // Asked again by hand, or after a restart: a few more tries.
            progress.empty = 0
        }
    }

    override fun writeExtra(o: JSONObject) {
        o.put("sec", Math.round(progress.sec))
        if (finished) o.put("short", copy.missingSec)
        o.put("copy", progress.toJson())
    }

    override fun transfer(target: RecTarget) {
        this.target = target
        val length = try { target.length() } catch (e: IOException) { throw e } catch (e: Throwable) {
            throw CopyProblem(NetworkFolder.describe(e))
        }
        // A file and how far it got belong together: without one of them, from the start.
        if (length == 0L) progress.restart(progress.link)
        val carriesOn = progress.mode.isNotEmpty()
        bytes = if (carriesOn) length else 0L
        try {
            target.open(carriesOn).use { out ->
                copy.go(bytes) { data ->
                    out.write(data)
                    bytes += data.size
                }
            }
        } catch (e: CopyRefused) {
            throw Fatal(e.message!!)
        }
        if (bytes == 0L) throw Fatal(CopyRefused.GONE)
        total = bytes
    }

    private var rate = 0L
    private var windowStart = 0L
    private var windowBytes = 0L

    private fun tick(n: Int) {
        allowed()
        total = copy.total
        // The speed limit: sleep off whatever ran ahead of the rate. Like watching follows the
        // length worked out so far, which moves a little with every piece: only a real change
        // starts a new window.
        var now = System.currentTimeMillis()
        val r = DownloadPolicy.rate(this)
        if (r == Long.MAX_VALUE || rate == 0L || Math.abs(r - rate) > rate / 10 || windowBytes / 20 > r) {
            rate = if (r == Long.MAX_VALUE) 0L else r
            windowStart = now
            windowBytes = 0L
        }
        if (rate > 0L) {
            windowBytes += n
            val due = windowBytes * 1000 / rate - (now - windowStart)
            if (due > 0) {
                Thread.sleep(minOf(due, 2000L))
                now = System.currentTimeMillis()
            }
        }
        checkpoint(now) {
            if (maxBytes in 1..bytes) throw Fatal("Recording size cap reached")
            val free = target.freeBytes()
            if (free != Long.MAX_VALUE && free < minFreeBytes) throw Fatal("Storage almost full")
        }
    }

    /** One GET, redirects followed (http <-> https too), the way the playlist's streams go. */
    private fun request(url: String, from: Long, to: Long): CopyAnswer {
        val home = hostOf(this.url)
        var at = url
        repeat(8) {
            allowed()
            val send = LinkedHashMap<String, String>()
            send["User-Agent"] = "VesperTV (Linux;Android ${Build.VERSION.RELEASE}) ExoPlayerLib/1.4.1"
            send["Accept"] = "*/*"
            for ((k, v) in headers) {
                // Tuliprox's own server only.
                if (k.equals("X-TP-Session-Id", ignoreCase = true) && hostOf(at) != home) continue
                send.keys.filter { it.equals(k, ignoreCase = true) }.forEach(send::remove)
                send[k] = v
            }
            if (from > 0 || to >= 0) send["Range"] = "bytes=$from-" + (if (to >= 0) "$to" else "")
            val a = connect(at, send)
            answer = a
            if (a.code in 300..399) {
                val loc = a.header("Location")
                a.close()
                if (loc == null) throw CopyProblem("redirect without Location")
                at = URL(URL(at), loc).toString()
                return@repeat
            }
            return a
        }
        throw CopyProblem("too many redirects")
    }

    private fun connect(at: String, send: Map<String, String>): CopyAnswer {
        val through = tunnel
        if (through.isNotEmpty()) {
            val engine = WireGuardEngine.current(through) ?: throw Pause()
            return Routed(at, StreamRoute.get(at, send, null, engine.first, engine.second))
        }
        if (dns.isNotEmpty()) return Routed(at, StreamRoute.get(at, send, dns, -1, null))
        val c = URL(at).openConnection() as HttpURLConnection
        c.instanceFollowRedirects = false
        c.connectTimeout = 20000
        c.readTimeout = 30000
        // The bytes as they are: a Range counts them.
        c.setRequestProperty("Accept-Encoding", "identity")
        for ((k, v) in send) c.setRequestProperty(k, v)
        return Plain(at, c)
    }

    private fun hostOf(link: String): String = try { URL(link).host } catch (_: Exception) { "" }

    private class Plain(override val url: String, private val c: HttpURLConnection) : CopyAnswer() {
        override val code: Int = c.responseCode
        override fun header(name: String): String? = c.getHeaderField(name)
        override val body: InputStream by lazy { c.inputStream }
        override fun drop() = c.disconnect()
    }

    private class Routed(override val url: String, private val r: StreamRoute.Reply) : CopyAnswer() {
        override val code: Int = r.code()
        override fun header(name: String): String? = r.header(name)
        override val body: InputStream by lazy { r.body() }
        override fun drop() = r.close()
    }
}
