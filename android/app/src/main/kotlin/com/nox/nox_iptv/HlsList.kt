// Copyright (C) 2026 VesperTV contributors
// SPDX-License-Identifier: GPL-3.0-only
package com.nox.nox_iptv

/** A piece of a segment list: a file, or [length] bytes [from] in one. */
data class HlsFile(val uri: String, val from: Long = 0L, val length: Long = -1L)

/**
 * One segment. [map] = the header the segments need in front of them (fragmented MP4);
 * [newMap] = not the segment before's.
 */
class HlsPart(
    val seq: Long,
    val file: HlsFile,
    val seconds: Double,
    val map: HlsFile?,
    val newMap: Boolean,
)

/** One line of a master list; [soundApart] = its sound comes in a stream of its own. */
class HlsVariant(val uri: String, val bandwidth: Long, val soundApart: Boolean)

/**
 * What saving a replay needs from an HLS playlist ([CatchupCopy]): the best variant of a master
 * list, or a media list's segments. The Dart twin is `HlsList` in lib/services/catchup_copy.dart
 * (same rules, same tests).
 */
class HlsList private constructor(
    val variants: List<HlsVariant>,
    val segments: List<HlsPart>,
    val ended: Boolean,
    /** Encrypted. */
    val locked: Boolean,
    /** The longest segment, seconds. */
    val target: Int,
) {
    /** The highest bandwidth with its sound in the same stream. */
    val best: String?
        get() {
            var top: HlsVariant? = null
            for (v in variants) {
                if (!v.soundApart && (top == null || v.bandwidth > top.bandwidth)) top = v
            }
            return top?.uri
        }

    companion object {
        private fun attr(line: String, name: String): String? =
            Regex("(?:^|[,:])$name=(\"[^\"]*\"|[^,]*)").find(line)?.groupValues?.get(1)?.replace("\"", "")

        fun parse(text: String): HlsList {
            val lines = text.lines().map { it.trim() }
            val apart = lines
                .filter {
                    it.startsWith("#EXT-X-MEDIA:") && attr(it, "TYPE") == "AUDIO" &&
                        !attr(it, "URI").isNullOrEmpty()
                }
                .map { attr(it, "GROUP-ID") ?: "" }.toSet()
            val variants = mutableListOf<HlsVariant>()
            val segments = mutableListOf<HlsPart>()
            var seq = 0L
            var target = 6
            var ended = false
            var locked = false
            var seconds = 0.0
            var stream: String? = null
            var map: HlsFile? = null
            var lastMap: HlsFile? = null
            var partLength: Long? = null
            var partFrom: Long? = null
            var partEnd = 0L
            for (line in lines) {
                if (line.isEmpty()) continue
                if (!line.startsWith("#")) {
                    val inf = stream
                    if (inf != null) {
                        val sound = attr(inf, "AUDIO")
                        variants.add(
                            HlsVariant(
                                line,
                                attr(inf, "BANDWIDTH")?.toLongOrNull() ?: 0L,
                                sound != null && sound in apart,
                            )
                        )
                        stream = null
                        continue
                    }
                    val length = partLength
                    val file = if (length == null) HlsFile(line) else HlsFile(line, partFrom ?: partEnd, length)
                    partEnd = if (length == null) 0L else file.from + file.length
                    segments.add(HlsPart(seq + segments.size, file, seconds, map, map != lastMap))
                    lastMap = map
                    seconds = 0.0
                    partLength = null
                    partFrom = null
                } else if (line.startsWith("#EXTINF:")) {
                    seconds = line.substring(8).substringBefore(',').trim().toDoubleOrNull() ?: 0.0
                } else if (line.startsWith("#EXT-X-STREAM-INF:")) {
                    stream = line.substring(18)
                } else if (line.startsWith("#EXT-X-MEDIA-SEQUENCE:")) {
                    seq = line.substring(22).trim().toLongOrNull() ?: 0L
                } else if (line.startsWith("#EXT-X-TARGETDURATION:")) {
                    val t = Math.round(line.substring(22).trim().toDoubleOrNull() ?: 0.0).toInt()
                    if (t > 0) target = t
                } else if (line.startsWith("#EXT-X-ENDLIST")) {
                    ended = true
                } else if (line.startsWith("#EXT-X-KEY:")) {
                    if ((attr(line, "METHOD") ?: "NONE") != "NONE") locked = true
                } else if (line.startsWith("#EXT-X-BYTERANGE:")) {
                    val p = line.substring(17).split('@')
                    partLength = p[0].trim().toLongOrNull()
                    partFrom = p.getOrNull(1)?.trim()?.toLongOrNull()
                } else if (line.startsWith("#EXT-X-MAP:")) {
                    val uri = attr(line, "URI")
                    val range = attr(line, "BYTERANGE")?.split('@')
                    map = uri?.let {
                        HlsFile(it, range?.getOrNull(1)?.toLongOrNull() ?: 0L, range?.get(0)?.toLongOrNull() ?: -1L)
                    }
                }
            }
            return HlsList(variants, segments, ended, locked, target)
        }
    }
}
