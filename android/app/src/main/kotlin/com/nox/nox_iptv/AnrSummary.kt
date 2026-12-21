package com.nox.nox_iptv

/**
 * Send log: what held the main thread when Android found VesperTV "not responding". Android 11+
 * keeps the thread dump of each one (`ApplicationExitInfo.getTraceInputStream`, plain text) and
 * only the app itself can read it. "not responding" alone didn't say which call waited
 * (LOG-TYR68L: a SHIELD, after every guide update).
 *
 * The main thread's stack, the stack of the thread holding the lock it waits for, and the names
 * of the threads that were writing to the storage at that moment.
 */
internal object AnrSummary {
    const val MAX_FRAMES = 28
    const val MAX_HOLDER_FRAMES = 14
    private const val MAX_LINES_READ = 60_000
    private const val MAX_TEXT = 220

    private class Dumped(val name: String, val tid: String?, val state: String) {
        val lines = ArrayList<String>()
    }

    private val header = Regex("^\"(.+?)\".*?(?:\\btid=(\\d+))?(?:\\s+(\\w+))?\\s*$")
    private val heldBy = Regex("held by thread (\\d+)")
    private val syncing = Regex("\\((?:__)?(?:fsync|fdatasync|msync)\\b")

    private fun clip(s: String): String =
        s.trim().let { if (it.length > MAX_TEXT) it.take(MAX_TEXT) + "\u2026" else it }

    fun summarize(text: Sequence<String>): List<String> {
        val threads = ArrayList<Dumped>()
        var subject: String? = null
        var open: Dumped? = null
        for (line in text.take(MAX_LINES_READ)) {
            if (line.startsWith("\"")) {
                val m = header.find(line)
                open = Dumped(m?.groupValues?.get(1) ?: "?", m?.groupValues?.get(2),
                    m?.groupValues?.get(3) ?: "").also { threads += it }
            } else if (line.isBlank()) {
                open = null
            } else if (open != null) {
                val s = line.trim()
                if (s.startsWith("at ") || s.startsWith("native:") || s.startsWith("- ") ||
                    s.startsWith("#")
                ) open.lines += s
            } else if (subject == null && line.startsWith("Subject:")) {
                subject = line
            }
        }
        val main = threads.firstOrNull { it.name == "main" }
            ?: return listOf("  (no main thread in the dump, ${threads.size} threads)")
        val out = ArrayList<String>()
        subject?.let { out += "  ${clip(it)}" }
        fun add(t: Dumped, max: Int) {
            out += "  thread ${t.name} ${t.state}".trimEnd()
            t.lines.take(max).forEach { out += "    ${clip(it)}" }
        }
        add(main, MAX_FRAMES)
        val holder = main.lines.firstNotNullOfOrNull { heldBy.find(it)?.groupValues?.get(1) }
        threads.firstOrNull { holder != null && it.tid == holder && it !== main }
            ?.let { add(it, MAX_HOLDER_FRAMES) }
        val writing = threads.filter { t -> t.lines.any { syncing.containsMatchIn(it) } }
        if (writing.isNotEmpty()) {
            out += "  writing to storage: " + writing.take(8).joinToString(", ") { it.name }
        }
        return out
    }
}
