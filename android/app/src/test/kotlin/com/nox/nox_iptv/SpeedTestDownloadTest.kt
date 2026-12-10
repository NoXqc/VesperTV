package com.nox.nox_iptv

import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import kotlin.concurrent.thread

/** Settings > Help > Speed test's native download, against a local server (never Cloudflare). */
class SpeedTestDownloadTest {
    private lateinit var server: ServerSocket
    private lateinit var base: String

    /** /__down = 2 MB then close, /endless = never ends, /busy = 429 with Retry-After. */
    private fun serve(socket: Socket) {
        socket.use { s ->
            val reader = s.getInputStream().bufferedReader()
            val path = reader.readLine()?.split(" ")?.getOrNull(1) ?: return
            while (reader.readLine()?.isNotEmpty() == true) {
            }
            val out = s.getOutputStream()
            val block = ByteArray(64 * 1024)
            try {
                when (path) {
                    "/__down" -> {
                        out.write(head("200 OK", "Content-Length: ${32 * block.size}"))
                        repeat(32) { out.write(block) }
                    }
                    "/endless" -> {
                        out.write(head("200 OK"))
                        while (true) out.write(block)
                    }
                    else -> out.write(head("429 Too Many Requests", "Retry-After: 3352", "Content-Length: 0"))
                }
                out.flush()
            } catch (_: Exception) {
            }
        }
    }

    private fun head(status: String, vararg lines: String): ByteArray =
        (listOf("HTTP/1.1 $status") + lines + listOf("Connection: close", "", ""))
            .joinToString("\r\n").toByteArray()

    @Before fun start() {
        server = ServerSocket(0, 50, InetAddress.getLoopbackAddress())
        thread(isDaemon = true) {
            while (!server.isClosed) {
                val s = try { server.accept() } catch (_: Exception) { break }
                thread(isDaemon = true) { serve(s) }
            }
        }
        base = "http://127.0.0.1:${server.localPort}"
    }

    @After fun end() = server.close()

    private fun waitFor(ms: Long, ok: () -> Boolean): Boolean {
        val until = System.currentTimeMillis() + ms
        while (System.currentTimeMillis() < until) {
            if (ok()) return true
            Thread.sleep(20)
        }
        return ok()
    }

    @Test fun countsEveryConnectionsBytesAndAsksAgain() {
        val d = SpeedTestDownload("$base/__down", 3)
        d.start()
        // More than one 2 MB answer per connection: each GETs again after the end.
        assertTrue(waitFor(5000) { d.bytes.get() > 3L * 2 * 1024 * 1024 })
        d.stop()
        assertTrue(waitFor(3000) { d.finished })
        val poll = d.poll()
        assertEquals(true, poll["finished"])
        assertEquals(emptyList<Any>(), poll["refusals"])
    }

    @Test fun stopEndsReadsThatWouldNeverEnd() {
        val d = SpeedTestDownload("$base/endless", 2)
        d.start()
        assertTrue(waitFor(3000) { d.bytes.get() > 0 })
        val t0 = System.currentTimeMillis()
        d.stop()
        assertTrue(waitFor(3000) { d.finished })
        assertTrue(System.currentTimeMillis() - t0 < 3000)
    }

    @Test fun aRefusalIsReportedWithItsWait() {
        val d = SpeedTestDownload("$base/busy", 2)
        d.start()
        assertTrue(waitFor(5000) { d.finished })
        assertEquals(listOf(listOf(429, "3352"), listOf(429, "3352")), d.poll()["refusals"])
        assertEquals(0L, d.bytes.get())
    }
}
