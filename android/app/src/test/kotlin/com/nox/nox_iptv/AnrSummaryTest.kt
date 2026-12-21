package com.nox.nox_iptv

import org.junit.Assert.*
import org.junit.Test

/** Send log says what the main thread waited for when VesperTV was "not responding" (LOG-TYR68L). */
class AnrSummaryTest {
    private val dump = """
        Subject: Input dispatching timed out (com.nox.nox_iptv/com.nox.nox_iptv.MainActivity)

        ----- pid 6120 at 2026-12-20 22:39:39 -----
        Cmd line: com.nox.nox_iptv

        DALVIK THREADS (71):
        "Signal Catcher" daemon prio=10 tid=6 Runnable
          | group="system" sCount=0 dsCount=0 flags=0 obj=0x1 self=0x2
          native: #00 pc 00000000004a0c5c  /apex/com.android.art/lib64/libart.so (art::DumpNativeStack+112)

        "main" prio=5 tid=1 Blocked
          | group="main" sCount=1 dsCount=0 flags=1 obj=0x71f0 self=0x7b
          at com.example.Store.get(Store.java:10)
          - waiting to lock <0x0d1> (a java.lang.Object) held by thread 23
          at android.os.Looper.loop(Looper.java:223)

        "Sqflite" prio=5 tid=23 Native
          | group="main" sCount=1 dsCount=0 flags=1 obj=0x72 self=0x7c
          native: #00 pc 000000000009ad18  /apex/com.android.runtime/lib64/bionic/libc.so (fdatasync+8)
          at android.database.sqlite.SQLiteConnection.nativeExecute(Native method)
    """.trimIndent()

    @Test fun mainItsLockHolderAndTheWriters() {
        val lines = AnrSummary.summarize(dump.lineSequence())
        assertTrue(lines[0].contains("Input dispatching timed out"))
        assertEquals("  thread main Blocked", lines[1])
        assertTrue(lines[2].contains("Store.get"))
        assertFalse("no scheduler details", lines.any { it.contains("sCount") })
        assertTrue(lines.contains("  thread Sqflite Native"))
        assertEquals("  writing to storage: Sqflite", lines.last())
        assertFalse(lines.any { it.contains("Signal Catcher") })
    }

    @Test fun aLongStackIsCut() {
        val long = "\"main\" prio=5 tid=1 Native\n" +
            (1..200).joinToString("\n") { "  at a.B.c(B.java:$it)" }
        assertEquals(AnrSummary.MAX_FRAMES + 1, AnrSummary.summarize(long.lineSequence()).size)
    }

    @Test fun anotherFormatSaysSo() {
        assertEquals(1, AnrSummary.summarize("garbage\nmore".lineSequence()).size)
        assertEquals(1, AnrSummary.summarize(emptySequence()).size)
    }
}
