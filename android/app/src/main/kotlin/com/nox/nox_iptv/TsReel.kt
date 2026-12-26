// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

/**
 * A TS stream's own clock (PCR): how many seconds went by, and the join between what the file has
 * and a new request from an earlier minute, which starts with seconds the file already holds. The
 * Dart twin is `TsReel` in lib/services/catchup_copy.dart (same rules, same tests).
 */
class TsReel(var lastPcr: Long = -1L, var seconds: Double = 0.0) {
    companion object {
        private const val PACKET = 188
        private const val WRAP = (1L shl 33) * 300
        private const val SYNC = 0x47.toByte()

        /** How much of a new answer is held at most while its clock is looked for. */
        private const val HOLD = 4 shl 20
        private val NOTHING = ByteArray(0)
    }

    private var pid = -1
    private var rest = NOTHING
    private var dropped = 0L

    /** 0 = copying, 1 = a new answer, its clock not seen yet, 2 = leaving out what the file has. */
    private var joining = 0

    /** The new answer starts within this many seconds before the file's end. */
    private var back = 0.0

    /** The next bytes are a new answer that starts [from] seconds into the programme. */
    fun join(from: Int) {
        pid = -1
        rest = NOTHING
        if (lastPcr < 0) return
        joining = 1
        back = seconds - from + 120
    }

    fun takeDropped(): Long = dropped.also { dropped = 0L }

    /** What's held when the answer ends. */
    fun rest(): ByteArray {
        if (joining == 2) {
            dropped += rest.size
            rest = NOTHING
        }
        if (joining != 1) return NOTHING
        joining = 0
        return rest.also { rest = NOTHING }
    }

    /** The part of [chunk] that belongs in the file. */
    fun keep(chunk: ByteArray): ByteArray {
        val data = if (rest.isEmpty()) chunk else rest + chunk
        if (joining == 0) {
            scan(data)
            return chunk
        }
        var i = 0
        while (i + PACKET <= data.size) {
            if (data[i] != SYNC) {
                i++
                continue
            }
            val pcr = pcrAt(data, i)
            if (pcr >= 0) {
                val d = between(lastPcr, pcr)
                // Another clock (or a gap): nothing to compare, all of it stays.
                val same = d > -back && d < 60
                if (joining == 1 && (!same || d > 0)) {
                    joining = 0
                    if (!same) lastPcr = -1L
                    scan(data)
                    return data
                }
                if (d > 0) {
                    joining = 0
                    dropped += i
                    val out = data.copyOfRange(i, data.size)
                    scan(out)
                    return out
                }
                joining = 2
            }
            i += PACKET
        }
        if (joining == 2) {
            dropped += i
            rest = data.copyOfRange(i, data.size)
            return NOTHING
        }
        if (data.size > HOLD) {
            joining = 0
            scan(data)
            return data
        }
        rest = data
        return NOTHING
    }

    private fun scan(data: ByteArray) {
        var i = 0
        while (i + PACKET <= data.size) {
            if (data[i] != SYNC) {
                i++
                continue
            }
            val pcr = pcrAt(data, i)
            if (pcr >= 0) {
                if (lastPcr >= 0) {
                    val d = between(lastPcr, pcr)
                    if (d > 0 && d < 2) seconds += d
                }
                lastPcr = pcr
            }
            i += PACKET
        }
        rest = if (i == data.size) NOTHING else data.copyOfRange(i, data.size)
    }

    private fun between(from: Long, to: Long): Double {
        var d = Math.floorMod(to - from, WRAP)
        if (d > WRAP / 2) d -= WRAP
        return d / 27e6
    }

    private fun pcrAt(b: ByteArray, i: Int): Long {
        val control = (b[i + 3].toInt() shr 4) and 0x3
        if (control != 2 && control != 3) return -1L
        if ((b[i + 4].toInt() and 0xFF) < 7 || (b[i + 5].toInt() and 0x10) == 0) return -1L
        val id = ((b[i + 1].toInt() and 0x1F) shl 8) or (b[i + 2].toInt() and 0xFF)
        if (pid < 0) pid = id
        if (id != pid) return -1L
        fun at(k: Int) = b[i + k].toLong() and 0xFF
        val base = (at(6) shl 25) or (at(7) shl 17) or (at(8) shl 9) or (at(9) shl 1) or (at(10) shr 7)
        return base * 300 + (((at(10) and 0x1) shl 8) or at(11))
    }
}
