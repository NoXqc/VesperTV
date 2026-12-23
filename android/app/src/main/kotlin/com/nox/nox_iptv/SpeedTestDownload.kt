// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only

package com.nox.nox_iptv

import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.Collections
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/**
 * Settings > Help > Speed test, the internet download on Android (Dart `SpeedTest._download`).
 *
 * Dart's HttpClient does TLS and hands every chunk to Dart: on the Homatics' small A55 cores it
 * topped out at ~188 Mbit/s over 4 isolates where the box's own curl read 795 Mbit/s on one
 * connection (owner's 1 Gbit line, 2026-12-10). Here each connection is a thread reading with
 * Android's native TLS into a 64 KB buffer; Dart only polls the byte count every 250 ms.
 *
 * [connections] threads each GET [url] again and again until [stop]. A 429 / 403 ends that
 * thread and is reported with its Retry-After (as the Dart worker's `[status, Retry-After]`);
 * any other failure is retried twice after 300 ms, then the thread ends.
 */
class SpeedTestDownload(
    private val url: String,
    private val connections: Int,
    /** Sent as Host: [url] is a WireGuard tunnel's relay port on this device. */
    private val host: String? = null,
) {
    val bytes = AtomicLong()
    private val ended = AtomicInteger()
    private val stopped = AtomicBoolean(false)
    private val live = Collections.synchronizedSet(mutableSetOf<HttpURLConnection>())
    private val threads = mutableListOf<Thread>()

    /** `[status, Retry-After or null]` for each refusal, in order. */
    val refusals: MutableList<List<Any?>> = Collections.synchronizedList(mutableListOf())

    val finished: Boolean get() = ended.get() >= connections

    fun start() {
        repeat(connections) { i ->
            threads += Thread({ run() }, "vesper-speedtest-$i").apply {
                isDaemon = true
                start()
            }
        }
    }

    /** Ends every connection at once: a thread blocked in a read gets an IOException. */
    fun stop() {
        stopped.set(true)
        synchronized(live) {
            for (c in live) {
                try {
                    c.disconnect()
                } catch (_: Throwable) {
                }
            }
        }
        for (t in threads) t.interrupt()
    }

    fun poll(): Map<String, Any?> = mapOf(
        "bytes" to bytes.get(),
        "finished" to finished,
        "refusals" to synchronized(refusals) { refusals.toList() },
    )

    private fun run() {
        val buffer = ByteArray(64 * 1024)
        var failures = 0
        try {
            while (!stopped.get()) {
                var conn: HttpURLConnection? = null
                var input: InputStream? = null
                var readToEnd = false
                try {
                    conn = (URL(url).openConnection() as HttpURLConnection).apply {
                        connectTimeout = 10_000
                        readTimeout = 10_000
                        // Byte counts are what came over the wire, like the Dart worker's
                        // autoUncompress = false.
                        setRequestProperty("Accept-Encoding", "identity")
                        useCaches = false
                        if (host != null) setRequestProperty("Host", host)
                    }
                    live += conn
                    if (stopped.get()) break
                    val status = conn.responseCode
                    if (status == 429 || status == 403) {
                        refusals += listOf(status, conn.getHeaderField("Retry-After"))
                        break
                    }
                    if (status != 200) throw java.io.IOException("HTTP $status")
                    input = conn.inputStream
                    while (!stopped.get()) {
                        val n = input.read(buffer)
                        if (n < 0) {
                            readToEnd = true
                            break
                        }
                        bytes.addAndGet(n.toLong())
                    }
                } catch (_: Throwable) {
                    if (stopped.get() || ++failures > 2) break
                    try {
                        Thread.sleep(300)
                    } catch (_: InterruptedException) {
                        break
                    }
                } finally {
                    try {
                        input?.close()
                    } catch (_: Throwable) {
                    }
                    // A response read to its end goes back to the connection pool (closing
                    // the stream does that): the next GET reuses the socket instead of a new
                    // TCP + TLS handshake and slow start for every 25 MB. Anything else
                    // (stop, an error) is cut.
                    conn?.let {
                        live -= it
                        if (!readToEnd || stopped.get()) it.disconnect()
                    }
                }
            }
        } finally {
            ended.incrementAndGet()
        }
    }

    companion object {
        private var current: SpeedTestDownload? = null

        /** Channel `vespertv/speedtest`: start {url, connections, host?} / poll / stop (both answer the poll map). */
        fun handle(call: MethodCall, result: MethodChannel.Result) {
            when (call.method) {
                "start" -> {
                    val url = call.argument<String>("url")
                    val n = call.argument<Int>("connections") ?: 4
                    if (url == null || n < 1) {
                        result.error("bad_args", "url and connections", null)
                        return
                    }
                    synchronized(this) {
                        current?.stop()
                        current = SpeedTestDownload(url, n, call.argument<String>("host"))
                            .also { it.start() }
                    }
                    result.success(true)
                }
                "poll" -> {
                    val now = synchronized(this) { current }
                    result.success(now?.poll())
                }
                "stop" -> {
                    // The last count with it: what Dart's result is taken from.
                    val last = synchronized(this) {
                        val was = current
                        current = null
                        was?.stop()
                        was?.poll()
                    }
                    result.success(last)
                }
                else -> result.notImplemented()
            }
        }
    }
}
